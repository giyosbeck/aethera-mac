import Foundation

/// A video or audio file → subtitles (.srt/.vtt) or text (.txt) next to it, all on this Mac with Telegram's tinyasr
/// (owner 2026-12-20, after a video editor found Whisper poor at Uzbek). One path for the notch shelf and Claude's
/// `transcribe_media` (MCPServer), so both give the same file. No AI request, no audio written anywhere.
enum MediaTranscriber {
    /// Which speech model hears the file.
    enum Language: String, CaseIterable, Sendable {
        case uzbek = "uz", russian = "ru", english = "en"
        /// Russian or English, whichever the model hears (Settings → Language: Russian or English).
        case russianOrEnglish = "ru,en"
        /// tinylid listens first and picks Uzbek or Russian/English (Settings → Language: Mixed).
        case auto

        /// Settings → Language → the file's language.
        nonisolated static func following(_ setting: AppSettings.AssistantLanguage) -> Language {
            switch setting {
            case .uzbek: .uzbek
            case .russian, .english: .russianOrEnglish
            case .automatic: .auto
            }
        }

        /// The saved setting, read without touching anything else (the MCP process is not the app).
        nonisolated static func saved(_ defaults: UserDefaults = .standard) -> Language {
            following(AppSettings.AssistantLanguage(rawValue: defaults.string(forKey: "assistant.language") ?? "")
                ?? (defaults.string(forKey: "dictation.language") == "uzbek" ? .uzbek : .automatic))
        }

        /// What Claude's tool takes: uz, ru, en or auto.
        nonisolated static func named(_ name: String?) -> Language? {
            switch name?.lowercased() {
            case "uz", "uzbek": .uzbek
            case "ru", "russian": .russian
            case "en", "english": .english
            case "auto", "mixed": .auto
            default: nil
            }
        }

        /// The model and its languages; nil for `auto` (tinylid decides).
        nonisolated var model: (TinyASR.Model, String)? {
            switch self {
            case .uzbek: (.uzbek, TinyASR.Model.uzbek.langs)
            case .russian: (.russianEnglish, "ru")
            case .english: (.russianEnglish, "en")
            case .russianOrEnglish: (.russianEnglish, TinyASR.Model.russianEnglish.langs)
            case .auto: nil
            }
        }
    }

    enum Stage: Sendable, Equatable { case reading, hearing }

    struct Output: Sendable {
        let file: URL
        /// The first lines of the file, for Claude's answer.
        let preview: String
        let language: String
        let audioSeconds: Double
        let seconds: Double
        let cues: Int
        let words: Int
    }

    enum Failure: Error, Equatable {
        case notFound
        case notMedia
        case unreadable
        case noAudio
        case tooLong
        case noSpeech
        case modelMissing
        case cannotWrite
    }

    /// One tinyasr for files, apart from dictation's: a long video never makes a key press wait.
    nonisolated static let engine = TinyASR(idleUnload: 60)

    /// `progress`: the stage and 0…1 of the whole job (reading ≈ first 10 %).
    static func run(_ url: URL, format: Subtitles.Format, language: Language,
                    progress: @escaping @Sendable (Stage, Double) -> Void = { _, _ in },
                    stop: @escaping @Sendable () -> Bool = { false }) async throws -> Output {
        let started = Date()
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.notFound }
        // Media names only, for Claude's tool too: a path it is handed (~/.ssh/…, a database) is never fed to a decoder.
        guard MediaAudio.isMedia(url) else { throw Failure.notMedia }
        guard TinyASR.isInstalled() else { throw Failure.modelMissing }
        let samples: [Float]
        do {
            samples = try await MediaAudio.samples(url, progress: { progress(.reading, $0 * 0.1) }, stop: stop)
        } catch MediaAudio.Failure.noAudio {
            throw Failure.noAudio
        } catch MediaAudio.Failure.tooLong {
            throw Failure.tooLong
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure.unreadable
        }
        guard samples.count > 1_600 else { throw Failure.noSpeech }
        let (model, langs) = await choose(language, samples)
        progress(.hearing, 0.1)
        let heard = try await engine.transcribeLong(samples, model: model, langs: langs,
                                                     progress: { progress(.hearing, 0.1 + $0 * 0.9) }, stop: stop)
        let uzbek = model == .uzbek
        let words = uzbek ? heard.words.map { .init(word: Subtitles.uzbekLetters($0.word), startTime: $0.startTime,
                                                     endTime: $0.endTime) } : heard.words
        guard !words.isEmpty else { throw Failure.noSpeech }
        let paragraphs = uzbek ? Subtitles.uzbekLetters(heard.paragraphs) : heard.paragraphs
        let text = Subtitles.render(format, words: words, paragraphs: paragraphs)
        let file = try save(text, beside: url, format: format)
        return Output(file: file, preview: preview(text), language: heard.language,
                      audioSeconds: Double(samples.count) / MediaAudio.sampleRate,
                      seconds: Date().timeIntervalSince(started),
                      cues: format == .text ? 0 : Subtitles.cues(words).count, words: words.count)
    }

    /// Mixed: tinylid on the file's speech picks the Uzbek model or the Russian/English one.
    static func choose(_ language: Language, _ samples: [Float]) async -> (TinyASR.Model, String) {
        if let fixed = language.model { return fixed }
        let heard = await AutoDictationEngine.language(samples)
        return AutoDictationEngine.asksUzbek(heard) && heard != nil
            ? (.uzbek, TinyASR.Model.uzbek.langs) : (.russianEnglish, TinyASR.Model.russianEnglish.langs)
    }

    /// Next to the media ("Talk.mp4" → "Talk.srt"), never over a file that is there ("Talk 2.srt"…); a folder Aethera
    /// can't write to sends it to ~/Documents/Aethera/Subtitles instead.
    nonisolated static func save(_ text: String, beside media: URL, format: Subtitles.Format) throws -> URL {
        let name = media.deletingPathExtension().lastPathComponent
        for folder in [media.deletingLastPathComponent(), fallbackFolder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let target = free(name, format.fileExtension, in: folder) else { continue }
            do {
                // withoutOverwriting: a file that appeared since `free` looked is never replaced.
                try Data(text.utf8).write(to: target, options: [.withoutOverwriting])
                return target
            } catch {
                continue
            }
        }
        throw Failure.cannotWrite
    }

    nonisolated static var fallbackFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Subtitles", isDirectory: true)
    }

    /// The first name not taken: "name.ext", "name 2.ext", … "name 99.ext".
    nonisolated static func free(_ name: String, _ ext: String, in folder: URL) -> URL? {
        (1...99).lazy.map { n in folder.appendingPathComponent(n == 1 ? "\(name).\(ext)" : "\(name) \(n).\(ext)") }
            .first { !FileManager.default.fileExists(atPath: $0.path) }
    }

    /// About the first dozen subtitles or the first ~800 characters of text.
    nonisolated static func preview(_ text: String) -> String {
        let blocks = text.components(separatedBy: "\n\n")
        let head = blocks.prefix(12).joined(separator: "\n\n")
        let cut = head.count > 800 ? String(head.prefix(800)) + "…" : head
        return blocks.count > 12 && !cut.hasSuffix("…") ? cut + "\n…" : cut
    }
}

/// "Stop" for work that runs outside a task (tinyasr's queue, AVFoundation's reads): set once, read anywhere.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isSet: Bool { lock.withLock { stopped } }
    func set() { lock.withLock { stopped = true } }

    func check() throws { if isSet { throw CancellationError() } }

    /// Work that knows nothing of this flag (an AI's answer, a download), given up as soon as the person presses Stop.
    func until<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try check()
        return try await withThrowingTaskGroup(of: T.self) { both in
            both.addTask(operation: work)
            both.addTask {
                while !self.isSet { try await Task.sleep(for: .milliseconds(150)) }
                throw CancellationError()
            }
            defer { both.cancelAll() }
            return try await both.next()!
        }
    }
}
