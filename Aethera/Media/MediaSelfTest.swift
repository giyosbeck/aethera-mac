import Foundation

/// `--selftest-media FILE [--format srt|vtt|text] [--lang uz|ru|en|auto]`: the shelf's and Claude's path on a real file,
/// one JSON line with where the file went, the times and the first lines.
enum MediaSelfTest {
    static func run(_ url: URL, format: String?, language: String?) async {
        let started = Date()
        guard let format = Subtitles.Format(rawValue: format ?? "srt"),
              let language = language.map({ MediaTranscriber.Language.named($0) }) ?? MediaTranscriber.Language.saved() else {
            print(#"{"error":"--format srt|vtt|text, --lang uz|ru|en|auto"}"#)
            return
        }
        let stages = StageClock()
        do {
            let out = try await MediaTranscriber.run(url, format: format, language: language,
                                                     progress: { stage, _ in stages.mark(stage) })
            let row: [String: Any] = [
                "file": out.file.path, "language": out.language, "audio_s": out.audioSeconds,
                "total_s": Date().timeIntervalSince(started), "read_s": stages.readSeconds(from: started),
                "cues": out.cues, "words": out.words, "preview": out.preview,
            ]
            let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])
            print(String(decoding: data, as: UTF8.self))
        } catch {
            print(#"{"error":"\#(MCPServer.message(error))"}"#)
        }
    }

    /// When the hearing stage started (reading the file is the rest).
    private final class StageClock: @unchecked Sendable {
        private let lock = NSLock()
        private var hearing: Date?
        func mark(_ stage: MediaTranscriber.Stage) {
            lock.withLock { if stage == .hearing, hearing == nil { hearing = Date() } }
        }
        func readSeconds(from start: Date) -> Double { lock.withLock { hearing.map { $0.timeIntervalSince(start) } ?? 0 } }
    }
}
