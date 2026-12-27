import Foundation

/// ffmpeg writing a file, for what AVFoundation can't do: open MKV or WebM, change tempo without drift, measure loudness.
/// The same limits as `FFmpegAudio`: the binary inside the app, local files only, real media containers only, no stdin.
enum VideoFFmpeg {
    enum Failure: Error { case missing, failed(String) }

    /// The log's end is returned: measurements are printed there. `output` nil: nothing is written (`-f null`).
    @discardableResult
    static func run(input: URL, _ arguments: [String], to output: URL?, executable: URL? = FFmpegAudio.bundled, stop: StopFlag? = nil,
                    progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        guard let executable else { throw Failure.missing }
        let job = FFmpegAudio.Job(executable: executable, arguments:
            ["-nostdin", "-hide_banner", "-nostats", "-y", "-progress", "pipe:1", "-protocol_whitelist", "file,pipe",
             "-format_whitelist", FFmpegAudio.containers, "-i", "file:" + input.path] + arguments + [output.map { "file:" + $0.path } ?? "-"])
        do { try job.process.run() } catch { throw Failure.missing }
        let watcher = Task.detached { [job] in
            while job.process.isRunning {
                if stop?.isSet == true || Task.isCancelled { job.process.terminate(); return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let out = job.output.fileHandleForReading
                while let chunk = try? out.read(upToCount: 4096), !chunk.isEmpty {
                    if let at = seconds(inProgress: String(decoding: chunk, as: UTF8.self)), let all = job.log.duration { progress(min(1, at / all)) }
                }
                job.exit.wait()
                job.finish()
                done.resume()
            }
        }
        watcher.cancel()
        if stop?.isSet == true || Task.isCancelled { throw CancellationError() }
        guard job.process.terminationStatus == 0 else { throw Failure.failed(String(job.log.text.suffix(400))) }
        return job.log.text
    }

    /// "out_time_us=1234567" → 1.234567.
    static func seconds(inProgress text: String) -> Double? {
        text.split(separator: "\n").last { $0.hasPrefix("out_time_us=") }.flatMap { Double($0.dropFirst(12)) }.map { $0 / 1_000_000 }
    }
}
