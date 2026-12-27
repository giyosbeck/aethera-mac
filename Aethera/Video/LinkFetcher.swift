import CryptoKit
import Foundation

/// A YouTube video → a file in the cache folder, with yt-dlp (Unlicense) and Deno (MIT), which YouTube's player needs.
/// Both change every few weeks, too often to be sealed into the app: they are fetched from their own GitHub releases the
/// first time a link is used, and only run when their SHA-256 is the one the release names.
actor LinkFetcher {
    enum Failure: Error, Equatable { case tools, unavailable(String), tooLong, live }

    struct Tool: Sendable {
        let name: String
        let release: URL
        let asset: String
        /// The file the release lists checksums in, or the asset's own.
        let sums: String
        /// What is inside a zip; nil: the asset is the program.
        let inside: String?

        static let ytdlp = Tool(name: "yt-dlp", release: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/")!,
                                asset: "yt-dlp_macos", sums: "SHA2-256SUMS", inside: nil)
        static let deno = Tool(name: "deno", release: URL(string: "https://github.com/denoland/deno/releases/latest/download/")!,
                               asset: "deno-aarch64-apple-darwin.zip", sums: "deno-aarch64-apple-darwin.zip.sha256sum", inside: "deno")
    }

    static let shared = LinkFetcher()
    /// Longest and largest that is fetched: a 1.5-hour talk at 1080p is about 2 GB.
    static let mostSeconds = 4 * 3600.0
    static let mostBytes = "6G"

    private let folder: URL

    init(folder: URL = VideoPaths.tools) { self.folder = folder }

    /// `progress`: 0…1. The file keeps the video's title, for the results' names.
    func fetch(_ link: VideoLink, to cache: URL, stop: StopFlag? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (file: URL, title: String) {
        let place = cache.appendingPathComponent("yt-\(link.id)", isDirectory: true)
        if let ready = Self.downloaded(in: place) { return ready }
        let program = try await tool(.ytdlp, stop) { progress($0 * 0.05) }
        let deno = try await tool(.deno, stop) { progress(0.05 + $0 * 0.05) }
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let run = try await Self.run(program, Self.arguments(link, deno: deno, to: place), stop: stop) { line in
            if let done = Self.percent(line) { progress(0.1 + done * 0.9) }
        }
        if stop?.isSet == true { throw CancellationError() }
        guard run.status == 0, let ready = Self.downloaded(in: place) else {
            try? FileManager.default.removeItem(at: place)
            // A program a few weeks old often can't read YouTube's new pages: the next try fetches the newest.
            try? FileManager.default.removeItem(at: program)
            throw Self.failure(run.text)
        }
        return ready
    }

    /// Every option is ours: no settings file, no plug-ins, no playlist, no live stream; H.264, which every Mac
    /// plays without converting, 1080 on the short side (a Short is 1080 × 1920).
    static func arguments(_ link: VideoLink, deno: URL, to folder: URL, ffmpeg: URL? = FFmpegAudio.bundled) -> [String] {
        ["--ignore-config", "--no-plugin-dirs", "--no-playlist", "--no-cache-dir", "--no-warnings", "--newline", "--no-mtime",
         "--js-runtimes", "deno:" + deno.path, "--match-filters", "!is_live & duration<\(Int(mostSeconds))", "--max-filesize", mostBytes,
         "-f", "bv*[vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b", "-S", "res:1080", "--merge-output-format", "mp4",
         "--restrict-filenames", "-o", folder.path + "/video.%(ext)s", "--print-to-file", "%(title)s", folder.path + "/title.txt"]
            + (ffmpeg.map { ["--ffmpeg-location", $0.path] } ?? []) + ["--", link.url.absoluteString]
    }

    private static func downloaded(in folder: URL) -> (file: URL, title: String)? {
        let file = folder.appendingPathComponent("video.mp4")
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 10_000 else { return nil }
        let title = (try? String(contentsOf: folder.appendingPathComponent("title.txt"), encoding: .utf8))?
            .split(separator: "\n").first.map(String.init) ?? "YouTube"
        return (file, title)
    }

    /// "[download]  42.3% of …" → 0.423. The sound follows the picture, so the bar runs twice; it only ever moves forward.
    static func percent(_ line: String) -> Double? {
        guard line.hasPrefix("[download]"), let end = line.firstIndex(of: "%") else { return nil }
        return line[..<end].split(separator: " ").last.flatMap { Double($0) }.map { $0 / 100 }
    }

    static func failure(_ text: String) -> Failure {
        if text.contains("does not pass filter") { return text.contains("is_live") && text.contains("live") && !text.contains("duration") ? .live : .tooLong }
        if text.contains("File is larger than max-filesize") { return .tooLong }
        let said = text.split(separator: "\n").last { $0.hasPrefix("ERROR:") }.map { String($0.dropFirst(6).trimmingCharacters(in: .whitespaces).prefix(200)) }
        return .unavailable(said ?? "")
    }

    // MARK: Tools

    private func tool(_ tool: Tool, _ stop: StopFlag?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let program = folder.appendingPathComponent(tool.name)
        if FileManager.default.isExecutableFile(atPath: program.path) { return program }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stop = stop ?? StopFlag()
            let (sums, _) = try await stop.until { try await URLSession.shared.data(from: tool.release.appendingPathComponent(tool.sums)) }
            guard let wanted = Self.sum(of: tool.asset, in: String(decoding: sums, as: UTF8.self)) else { throw Failure.tools }
            let (file, _) = try await stop.until { try await URLSession.shared.download(from: tool.release.appendingPathComponent(tool.asset)) }
            defer { try? FileManager.default.removeItem(at: file) }
            progress(0.9)
            guard try Self.sha256(file) == wanted else { throw Failure.tools }
            var ready = file
            if let inside = tool.inside {
                let box = folder.appendingPathComponent("unpacked-\(UUID().uuidString)", isDirectory: true)
                defer { try? FileManager.default.removeItem(at: box) }
                let unzip = try await Self.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", file.path, box.path], stop: stop) { _ in }
                ready = box.appendingPathComponent(inside)
                guard unzip.status == 0, FileManager.default.fileExists(atPath: ready.path) else { throw Failure.tools }
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ready.path)
                _ = try FileManager.default.replaceItemAt(program, withItemAt: ready)
            } else {
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ready.path)
                _ = try FileManager.default.replaceItemAt(program, withItemAt: ready)
            }
            progress(1)
            return program
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure.tools
        }
    }

    /// "<hash>  <name>" (one per line; Deno's own file has just the one).
    static func sum(of asset: String, in list: String) -> String? {
        list.split(separator: "\n").lazy.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
            .first { $0.count >= 2 && ($0[1] == asset || $0[1] == "*" + asset) }
            .map { $0[0].lowercased() }.flatMap { $0.count == 64 ? $0 : nil }
    }

    static func sha256(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// A clean environment: nothing on the person's PATH is used, so what works here works on every Mac.
    private static func run(_ program: URL, _ arguments: [String], stop: StopFlag?, line: @escaping @Sendable (String) -> Void) async throws -> (status: Int32, text: String) {
        let process = Process(), pipe = Pipe(), exit = ProcessExit(process)
        process.executableURL = program
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { throw Failure.tools }
        nonisolated(unsafe) let running = process
        let watcher = Task.detached {
            while running.isRunning {
                if stop?.isSet == true { running.terminate(); return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { watcher.cancel() }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                var text = "", rest = ""
                while let chunk = try? pipe.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
                    rest += String(decoding: chunk, as: UTF8.self)
                    var lines = rest.components(separatedBy: "\n")
                    rest = lines.removeLast()
                    lines.forEach(line)
                    text = String((text + lines.joined(separator: "\n") + "\n").suffix(8_000))
                }
                exit.wait()
                done.resume(returning: (running.terminationStatus, text + rest))
            }
        }
    }
}
