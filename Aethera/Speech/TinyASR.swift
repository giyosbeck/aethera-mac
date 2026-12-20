import Foundation

/// Whether speech can be turned into text on this Mac. Owner 2026-12-03, after trying Telegram's models on his iPhone
/// ("these 3 models are very good — swap Aethera's speech recognition for them"): tinyasr, with its models on this Mac
/// (scripts/build-tinyasr.sh). Every build carries tinyasr since 2026-12-04, when Aethera Mac went GPL-3.0 (tinyasr and
/// its models are GPL-3.0) and Kotib was removed; Parakeet went the same day ("the old STT models are no longer
/// needed"), so without these models nothing is heard (`TinyASR.Failure.modelMissing`).
enum SpeechEngine {
    nonisolated static var tinyasr: Bool { TinyASR.isInstalled() }
}

extension ModelPaths {
    /// tinyasr's models: en-ru-uk.tzf, uz.tzf and the Silero VAD they split audio with. Inside the app since 2026-12-04
    /// (scripts/build.sh bundles them: with Parakeet gone, a Mac without them hears nothing); else where
    /// scripts/build-tinyasr.sh installs them (tests, older builds).
    static var tinyasr: URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("tinyasr", isDirectory: true),
           TinyASR.isInstalled(at: bundled) {
            return bundled
        }
        return root.appendingPathComponent("tinyasr", isDirectory: true)
    }
}

/// Telegram's on-device speech recognition (github.com/dkaraush/tinyasr @ 25cfa0b, GPL-3.0-or-later — so Aethera Mac
/// is GPL-3.0 too). Since 25cfa0b its tinypar model (tinypar.tpar, optional) writes line and paragraph breaks into a
/// piece over 300 characters: `Result.paragraphs` has them, `text` and `words` never do.
/// Measured before the switch on the owner's own Uzbek (chatgpt-15-daqiqa reference, claude_resolve_editor
/// scripts/stt_eval.py): WER 7.5% against Kotib's 10.4%, 12 minutes of audio in 10.5 s on 4 performance cores.
///
/// Recorded audio, whole: the full-context file pass (beam 0 = tinyasr's default, 4). Each model has its own serial queue — one call at a
/// time per model, the C calls never run on an actor's executor — so Russian/English and Uzbek can run side by side.
/// Models load on first use and are released after `idleUnload` unused unless kept loaded (Aethera listening).
final class TinyASR: @unchecked Sendable {
    enum Model: String, CaseIterable, Sendable {
        case russianEnglish = "en-ru-uk"
        case uzbek = "uz"

        /// Russian or English, the surer of the two (each pass runs in both); Uzbek in Latin letters.
        var langs: String { self == .russianEnglish ? "en,ru" : "uz-Latn" }
    }

    /// A word and where it was said, in seconds from the start of the audio (used to keep one copy of a word said
    /// twice — `firstCopy`).
    struct WordTiming: Sendable, Equatable {
        let word: String
        let startTime: TimeInterval
        let endTime: TimeInterval
    }

    struct Result: Sendable {
        let text: String
        let words: [WordTiming]
        /// `text` with tinypar's line and paragraph breaks ("\n", "\n\n") — only dictation types these.
        let paragraphs: String
        /// The language the model settled on ("en", "ru", "uz-Latn").
        let language: String
        let seconds: TimeInterval
    }

    enum Failure: Error, Equatable {
        case modelMissing(String)
        case loadFailed(String)
    }

    static let shared = TinyASR()

    nonisolated static func isInstalled(at folder: URL = ModelPaths.tinyasr) -> Bool {
        ["en-ru-uk.tzf", "uz.tzf", "silero_vad.onnx"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    /// One model's state. Everything in it is touched only on its `queue`.
    private final class Slot: @unchecked Sendable {
        let model: Model
        let queue: DispatchQueue
        var pointer: OpaquePointer?
        var lastUse = Date.distantPast
        var keepLoaded = false
        var watching = false
        init(_ model: Model) {
            self.model = model
            queue = DispatchQueue(label: "uz.aethera.tinyasr.\(model.rawValue)", qos: .userInitiated)
        }
    }

    private let slots: [Model: Slot]
    private let folder: URL
    private let idleUnload: TimeInterval

    init(folder: URL = ModelPaths.tinyasr, idleUnload: TimeInterval = 300) {
        self.folder = folder
        self.idleUnload = idleUnload
        slots = Dictionary(uniqueKeysWithValues: Model.allCases.map { ($0, Slot($0)) })
    }

    func warmUp(_ model: Model) async throws {
        try await onQueue(model) { slot in _ = try self.load(slot) }
    }

    func setKeepLoaded(_ on: Bool, model: Model) {
        guard let slot = slots[model] else { return }
        slot.queue.async { slot.keepLoaded = on }
    }

    /// `langs`: only these of the model's languages ("ru"); nil = all it is asked for.
    func transcribe(_ samples: [Float], model: Model, langs: String? = nil) async throws -> Result {
        try await onQueue(model) { slot in try self.run(samples, slot, langs ?? model.langs) }
    }

    /// A whole recording — a video or audio file dropped on the shelf, or Claude's `transcribe_media` (`MediaTranscriber`)
    /// — in one file pass. Words keep the model's own letters (Uzbek ö ğ ç ş ʼ; `Subtitles.uzbekLetters` writes them).
    /// `progress` gets tinyasr's 0…1 after each piece; between pieces the pass stops once `stop` says so
    /// (CancellationError). The caller keeps its own instance, so a long file never holds up dictation's queue.
    func transcribeLong(_ samples: [Float], model: Model, langs: String? = nil,
                        progress: @escaping @Sendable (Double) -> Void,
                        stop: @escaping @Sendable () -> Bool) async throws -> Result {
        try await onQueue(model) { slot in
            let models = try self.load(slot)
            let start = ContinuousClock.now
            let audio = Self.padded(samples, Self.pad)
            let file = audio.withUnsafeBufferPointer {
                tinyasr_file_new(models, $0.baseAddress, $0.count, langs ?? model.langs, 0)
            }
            guard let file else { throw Failure.loadFailed("tinyasr_file_new returned NULL") }
            defer { tinyasr_file_free(file) }
            var words: [WordTiming] = []
            while let piece = tinyasr_file_next(file) {
                words += Self.words(json: String(cString: piece), uzbek: false, shift: Double(Self.pad) / 16_000)
                let done = tinyasr_file_progress(file)
                if done >= 0 { progress(Double(done)) }
                if stop() { throw CancellationError() }
            }
            let language = tinyasr_file_lang(file).map { String(cString: $0) } ?? ""
            slot.lastUse = .now
            let elapsed = start.duration(to: .now)
            let spoken = words.filter { !Self.isBreak($0.word) }
            return Result(text: spoken.map(\.word).joined(separator: " "), words: spoken,
                          paragraphs: Self.paragraphs(words), language: language,
                          seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
        }
    }

    // MARK: - On the model's queue

    private func onQueue<T: Sendable>(_ model: Model, _ work: @escaping @Sendable (Slot) throws -> T) async throws -> T {
        guard let slot = slots[model] else { throw Failure.modelMissing(model.rawValue) }
        return try await withCheckedThrowingContinuation { continuation in
            slot.queue.async {
                continuation.resume(with: Swift.Result { try work(slot) })
            }
        }
    }

    private func load(_ slot: Slot) throws -> OpaquePointer {
        slot.lastUse = .now
        if let pointer = slot.pointer { return pointer }
        let asrURL = folder.appendingPathComponent("\(slot.model.rawValue).tzf")
        let vadURL = folder.appendingPathComponent("silero_vad.onnx")
        guard let asr = try? Data(contentsOf: asrURL), let vad = try? Data(contentsOf: vadURL) else {
            throw Failure.modelMissing(asrURL.lastPathComponent)
        }
        var err = [CChar](repeating: 0, count: 256)
        let errCount = err.count
        let pointer = asr.withUnsafeBytes { a in
            vad.withUnsafeBytes { v in
                tinyasr_load(a.bindMemory(to: UInt8.self).baseAddress, a.count,
                             v.bindMemory(to: UInt8.self).baseAddress, v.count, &err, errCount)
            }
        }
        guard let pointer else { throw Failure.loadFailed(String(cString: err)) }
        // Half the performance cores each: Russian/English and Uzbek run side by side in Mixed mode.
        tinyasr_set_threads(pointer, Self.threads)
        // Paragraph breaks (tinypar): without its file every piece simply comes back without them.
        if let para = try? Data(contentsOf: folder.appendingPathComponent("tinypar.tpar")) {
            let bound = para.withUnsafeBytes {
                tinyasr_set_para(pointer, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &err, errCount)
            }
            if bound != 1 { Log.app.error("tinypar not loaded: \(String(cString: err), privacy: .public)") }
        }
        slot.pointer = pointer
        Log.app.notice("tinyasr \(slot.model.rawValue, privacy: .public) loaded")
        watch(slot)
        return pointer
    }

    private func run(_ samples: [Float], _ slot: Slot, _ langs: String) throws -> Result {
        let models = try load(slot)
        let start = ContinuousClock.now
        var words: [WordTiming] = []
        var language = ""
        if !samples.isEmpty {
            (words, language) = try pass(models, Self.padded(samples, Self.pad), slot, langs, shift: Self.pad)
            // A short word its VAD missed (`retriesShort`): once with a second of silence each side, then said twice —
            // that only when Silero (sherpa-onnx's, as dictation uses) hears speech, so noise isn't doubled into words.
            if words.isEmpty, Self.retriesShort(samples.count) {
                (words, language) = try pass(models, Self.padded(samples, Self.longPad), slot, langs, shift: Self.longPad)
                if words.isEmpty, SpeechEndpointer.containsSpeech(Self.padded(samples, Self.pad)) != false {
                    let twice = try pass(models, Self.twice(samples), slot, langs, shift: Self.pad)
                    (words, language) = (Self.firstCopy(twice.words, samples: samples.count), twice.language)
                }
            }
        }
        slot.lastUse = .now
        let elapsed = start.duration(to: .now)
        let spoken = words.filter { !Self.isBreak($0.word) }
        return Result(text: spoken.map(\.word).joined(separator: " "), words: spoken,
                      paragraphs: Self.paragraphs(words), language: language,
                      seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    /// tinypar's breaks come as words of their own: "\n" (new line) and "\n\n" (new paragraph).
    nonisolated static func isBreak(_ word: String) -> Bool { word == "\n" || word == "\n\n" }

    /// Words joined by spaces, with each break in place of the space before the word it starts.
    nonisolated static func paragraphs(_ words: [WordTiming]) -> String {
        words.reduce(into: "") { out, w in
            if isBreak(w.word) {
                out += out.isEmpty ? "" : w.word
            } else {
                if !out.isEmpty, out.last != "\n" { out += " " }
                out += w.word
            }
        }
    }

    /// One file pass over `audio` (already padded by `shift` samples in front): its words, timed from the caller's
    /// first sample, and the language tinyasr settled on.
    private func pass(_ models: OpaquePointer, _ audio: [Float], _ slot: Slot, _ langs: String,
                      shift: Int) throws -> (words: [WordTiming], language: String) {
        let file = audio.withUnsafeBufferPointer { tinyasr_file_new(models, $0.baseAddress, $0.count, langs, 0) }
        guard let file else { throw Failure.loadFailed("tinyasr_file_new returned NULL") }
        defer { tinyasr_file_free(file) }
        var words: [WordTiming] = []
        while let piece = tinyasr_file_next(file) {
            words += Self.words(json: String(cString: piece), uzbek: slot.model == .uzbek, shift: Double(shift) / 16_000)
        }
        return (words, tinyasr_file_lang(file).map { String(cString: $0) } ?? "")
    }

    /// Releases the model after `idleUnload` unused, unless it is kept loaded. One watcher per load.
    private func watch(_ slot: Slot) {
        guard !slot.watching else { return }
        slot.watching = true
        let idle = idleUnload
        slot.queue.asyncAfter(deadline: .now() + idle) { [weak self] in self?.unloadIfIdle(slot) }
    }

    private func unloadIfIdle(_ slot: Slot) {
        slot.watching = false
        guard let pointer = slot.pointer else { return }
        if slot.keepLoaded || Date.now.timeIntervalSince(slot.lastUse) < idleUnload {
            watch(slot)
            return
        }
        tinyasr_free(pointer)
        slot.pointer = nil
        Log.app.notice("tinyasr \(slot.model.rawValue, privacy: .public) released")
    }

    // MARK: - Pure (tested)

    /// Half a second of silence each side of the audio. Silero VAD (inside tinyasr) misses speech that starts at the
    /// very first sample: 6 of 29 synthetic commands came back with no words at all unpadded, 0 of 29 padded
    /// (2026-12-03) — and a dictation key press can start that close to the first word.
    nonisolated static let pad = 8_000

    /// One short word can still slip past its VAD, padded: "Да", "Нет", "Stop", "Yes" came back empty on 4–5 of 12 `say`
    /// clips — and a spoken yes/no to "Shall I send it?" must not vanish. Parakeet caught those until 2026-12-04; now a
    /// clip of up to 3 s that comes back empty is heard again, with a second of silence each side (10/12 on those
    /// clips), then said twice in a row, keeping the first copy's words (12/12; measured 2026-12-04 in a Rust harness on
    /// tinyasr 074a327, and 12/12 through the built app, 0.35–0.79 s for a word that needed a retry against ~0.2 s).
    /// On the owner's real short clips Parakeet heard and tinyasr didn't, it gets words back on 19 of 74, mostly not
    /// Parakeet's (CLAUDE.md). Silence stays silence: each pass only finds nothing again.
    nonisolated static func retriesShort(_ samples: Int) -> Bool { samples > 0 && samples <= 16_000 * 3 }

    nonisolated static let longPad = 16_000
    /// Between the two copies of a short clip.
    nonisolated static let gap = 4_000

    nonisolated static func padded(_ samples: [Float], _ pad: Int) -> [Float] {
        let silence = [Float](repeating: 0, count: pad)
        return silence + samples + silence
    }

    /// `pad` · clip · `gap` · clip · `pad`: heard as one phrase, the word gets past the VAD.
    nonisolated static func twice(_ samples: [Float]) -> [Float] {
        let silence = [Float](repeating: 0, count: pad)
        return silence + samples + [Float](repeating: 0, count: gap) + samples + silence
    }

    /// The words of one copy in `twice` (times from the clip's start; the second copy starts at `samples` + `gap`):
    /// the first copy's, or the second's moved back when only that one was heard — without the comma the model puts
    /// after a word it hears again ("Да, да").
    nonisolated static func firstCopy(_ words: [WordTiming], samples: Int) -> [WordTiming] {
        let boundary = Double(samples + gap / 2) / 16_000
        let shift = Double(samples + gap) / 16_000
        var copy = words.filter { $0.startTime < boundary }
        if copy.isEmpty {
            copy = words.map {
                WordTiming(word: $0.word, startTime: max(0, $0.startTime - shift), endTime: max(0, $0.endTime - shift))
            }
        }
        return copy.enumerated().map { i, w in
            i == copy.count - 1 && w.word.hasSuffix(",")
                ? WordTiming(word: String(w.word.dropLast()), startTime: w.startTime, endTime: w.endTime) : w
        }
    }

    /// One piece's words: tinyasr's JSON array of {"text","start","end"} (seconds from the audio's start), moved back
    /// by `shift` (the padding) so times count from the caller's first sample.
    nonisolated static func words(json: String, uzbek: Bool, shift: Double = 0) -> [WordTiming] {
        struct Word: Decodable { let text: String; let start: Double; let end: Double }
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONDecoder().decode([Word].self, from: data) else { return [] }
        return parsed.compactMap {
            let text = uzbek ? uzbekSpelling($0.text) : $0.text
            return text.isEmpty ? nil
                : WordTiming(word: text, startTime: max(0, $0.start - shift), endTime: max(0, $0.end - shift))
        }
    }

    /// The Uzbek model writes ö ğ ç ş and ʼ (its training spelling); Aethera's Uzbek is the official Latin alphabet,
    /// written with a plain apostrophe as Kotib wrote it (o' g' ch sh ma'lum) — UzbekText and the voices expect that.
    nonisolated static func uzbekSpelling(_ text: String) -> String {
        let pairs: [(String, String)] = [("ö", "o'"), ("Ö", "O'"), ("ğ", "g'"), ("Ğ", "G'"),
                                         ("ç", "ch"), ("Ç", "Ch"), ("ş", "sh"), ("Ş", "Sh"), ("ʼ", "'")]
        return pairs.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static let threads: UInt32 = {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let found = sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0 && cores > 0
        return max(2, UInt32(found ? cores : 4) / 2)
    }()
}
